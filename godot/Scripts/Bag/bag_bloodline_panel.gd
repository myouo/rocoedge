extends Control
class_name RocoEdgeBagBloodlinePanel

## The bloodline badge on the pet card, its bubble, and the talent chooser.
## Scenes/BagBloodlinePanel.tscn owns every node; this fills in the names, the
## descriptions and the awakening materials the catalog supplies.

signal chooser_opening

const Choices = preload("res://Scripts/Bag/bloodline_choices.gd")
const Action = Choices.Action
const TALENT_NONE_TEXTURE := preload("res://Assets/Official/Bag/talent-0.png")
const REMOVE_BLOOD_INDEX := 4
## The chooser shows one page of three options, the same page the archive authors.
const OPTION_COUNT := 3
## Frames the archive ships per option button, in the order it lists them.
const FACE_NEEDED := 0
const FACE_FREE := 1
const FACE_EQUIPPED := 2
const FACE_COUNT := 3
const MATERIAL_ROWS := 32
const MATERIAL_TITLE := "觉醒材料"

var _host: Variant = null
var _view: RocoEdgeBagBloodlineSceneBindings
var _binding := RocoEdgeHostBinding.new()
var _catalog: RocoEdgeOfficialCatalog
# Retained intent identity only; current values are always read from the host roster.
var _selected_pet: RocoEdgeSpirit
var _query_ticket: RocoEdgeRequestTicket
var _mutation_ticket: RocoEdgeRequestTicket
var _choices: Choices
var _page: int:
	get: return _selected / OPTION_COUNT
var _selected := 0
var _pending_awaken: RocoEdgeBloodGiftOption
var _choices_ready: bool:
	get: return _choices != null

func _ready() -> void:
	_view = RocoEdgeBagBloodlineSceneBindings.bind(self)
	_view.badge.mouse_entered.connect(_show_tooltip)
	_view.badge.mouse_exited.connect(_view.tooltip_close.start)
	_view.tooltip.mouse_entered.connect(_view.tooltip_close.stop)
	_view.tooltip.mouse_exited.connect(_view.tooltip_close.start)
	_view.tooltip_close.timeout.connect(_view.tooltip.hide)
	_view.badge.pressed.connect(_open_chooser)
	_view.chooser.gui_input.connect(_on_chooser_input)
	_view.blocker.gui_input.connect(_on_chooser_input)
	_view.close.pressed.connect(_dismiss)
	_view.previous.pressed.connect(_change_page.bind(-1))
	_view.next.pressed.connect(_change_page.bind(1))
	_view.confirmation.confirmed.connect(_confirm_awaken)
	_view.confirmation.canceled.connect(func() -> void: _pending_awaken = null)
	for index in range(OPTION_COUNT):
		_view.options[index].selection.gui_input.connect(_select_input.bind(index))
		_view.options[index].button.pressed.connect(_choose.bind(index))
	_render_badge()


func set_catalog(catalog: RocoEdgeOfficialCatalog) -> void:
	_catalog = catalog


func _pet_snapshot() -> RocoEdgeSpirit:
	if _host == null or _selected_pet == null:
		return null
	for spirit: RocoEdgeSpirit in _host.pet_bag_snapshot():
		if _same_pet(spirit, _selected_pet):
			return spirit
	return null


func _blood_gift_busy() -> bool:
	if _host == null:
		return false
	for operation: int in [RocoEdgeRequestOperation.BLOOD_GIFT_QUERY, RocoEdgeRequestOperation.BLOOD_GIFT_AWAKEN, RocoEdgeRequestOperation.BLOOD_GIFT_EQUIP]:
		if _host.pending_operation(operation):
			return true
	return false


func bind(runtime_host: Variant) -> void:
	if _host == runtime_host:
		return
	unbind()
	_host = runtime_host
	if _host == null:
		return
	_binding.connect_to(_host, &"pet_blood_gift_snapshot_ready", _on_blood_gift_ready, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"pet_blood_gift_failed", _on_blood_gift_failed, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"account_state_changed", _on_account_state_changed, CONNECT_DEFERRED)
	_view.badge_icon.bind(runtime_host)
	for option in _view.options: option.icon.bind(runtime_host)
	for row in _view.material_rows: row.icon.bind(runtime_host)
	_render_badge()


func _on_account_state_changed() -> void:
	if _host == null or (_host.has_method("account_session_online") and not bool(_host.account_session_online())):
		on_session_disconnected()


func on_session_disconnected() -> void:
	if _query_ticket == null and _mutation_ticket == null:
		return
	_query_ticket = null
	_mutation_ticket = null
	if _view != null and _view.chooser != null and _view.chooser.visible:
		_render_choices()


func unbind() -> void:
	_dismiss()
	_selected_pet = null
	_binding.disconnect_all()
	_host = null
	_view.badge_icon.bind(null)
	for option in _view.options:
		option.icon.bind(null)
	for row in _view.material_rows: row.icon.bind(null)


func _exit_tree() -> void:
	unbind()


func show_pet(pet: RocoEdgeSpirit) -> void:
	if pet == null:
		_selected_pet = null
		_dismiss()
		_render_badge()
		return
	if not _same_pet(_selected_pet, pet): _dismiss()
	_selected_pet = pet
	_render_badge()


func _on_chooser_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if not _view.background.get_global_rect().has_point(_view.chooser.get_global_transform() * event.position):
			_dismiss()
			get_viewport().set_input_as_handled()


func _same_pet(left: RocoEdgeSpirit, right: RocoEdgeSpirit) -> bool:
	return left != null and right != null and left.id() == right.id() and left.caught_time() == right.caught_time() and left.bag_index() == right.bag_index()


func _render_badge() -> void:
	if _view.badge == null: return
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.badge, _pet_snapshot() == null)
	var talent_type := _pet_snapshot().talent_type() if _pet_snapshot() != null else 0
	# H5 SpiritInformationBar.setTalent hides the bloodline slot for 0 and for the
	# cancelled-bloodline sentinel 200; talentDes has no 200 entry to name.
	if talent_type <= 0 or talent_type == 200:
		_view.badge_icon.show_local(TALENT_NONE_TEXTURE)
		_view.tooltip_text.text = "精灵暂未发现\n有血脉天赋能力"
	else:
		_view.badge_icon.load_key(RocoEdgeResourceKey.bloodline_icon(talent_type))
		var definition := _catalog.bloodline(talent_type)
		var name := definition.name if not definition.name.is_empty() else "血脉 %d" % talent_type
		_view.tooltip_text.text = "血脉天赋：%s\n%s\n%s" % [name, definition.description, "已觉醒" if _pet_snapshot().talent_level() > 0 else "尚未觉醒"]
	_show_activation(_view.badge_icon, talent_type > 0 and talent_type != 200 and _pet_snapshot() != null and _pet_snapshot().talent_level() > 0)


func _show_tooltip() -> void:
	if _pet_snapshot() == null: return
	_view.tooltip_close.stop()
	_view.tooltip.visible = true


func _open_chooser() -> void:
	if _pet_snapshot() == null or _host == null or _blood_gift_busy(): return
	_activate_chooser()
	_request_choices()


func _request_choices() -> void:
	_choices = null
	var admission: RocoEdgeRequestAdmission = _host.pet_query_blood_gift_ticket(_pet_snapshot().bag_index())
	_query_ticket = admission.ticket()
	if _query_ticket == null:
		_view.status.text = _admission_message(admission, "读取血脉选项")
	_render_choices()


## The admission already names why nothing was scheduled; format it at the display boundary.
func _admission_message(admission: RocoEdgeRequestAdmission, action: String) -> String:
	match admission.status():
		RocoEdgeRequestAdmission.STATUS_ALREADY_PENDING:
			return "正在处理上一项血脉操作，请稍候。"
		RocoEdgeRequestAdmission.STATUS_TEMPORARILY_UNAVAILABLE:
			return "%s需要连接服务器后再试。" % action
		RocoEdgeRequestAdmission.STATUS_CAPACITY:
			var capacity := admission.capacity()
			return "当前请求过多（%d/%d），请稍后重试。" % [capacity.in_flight(), capacity.limit()]
		RocoEdgeRequestAdmission.STATUS_REJECTED:
			var error := admission.error()
			return "%s失败：%s" % [action, error.message()]
	return "%s失败，请稍后重试。" % action


func _activate_chooser() -> void:
	chooser_opening.emit()
	_view.tooltip.visible = false
	_selected = 0
	_choices = null
	_view.chooser.visible = true
	_view.status.text = "正在读取官方血脉选项…"
	_render_choices()


func _on_blood_gift_ready(id: int, operation: int, snapshot: RocoEdgeBloodGiftSnapshot) -> void:
	if not _view.chooser.visible or _pet_snapshot() == null or snapshot.position() != _pet_snapshot().bag_index():
		return
	if operation == RocoEdgeBloodGiftSnapshot.QUERY:
		if _query_ticket == null or _query_ticket.request_id() != id: return
		_query_ticket = null
		_choices = Choices.new(snapshot.equipped_index(), snapshot.options())
		_selected = clampi(_selected, 0, _choices.count() - 1)
		_view.status.text = ""
		_render_choices()
	elif operation == RocoEdgeBloodGiftSnapshot.AWAKEN or operation == RocoEdgeBloodGiftSnapshot.EQUIP:
		if _mutation_ticket == null or _mutation_ticket.request_id() != id: return
		_mutation_ticket = null
		if operation == RocoEdgeBloodGiftSnapshot.EQUIP:
			_dismiss()
		else:
			_choices = Choices.new(snapshot.equipped_index(), snapshot.options())
			_selected = clampi(_selected, 0, _choices.count() - 1)
			_view.status.text = ""
			_render_choices()


func _on_blood_gift_failed(id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	if operation == RocoEdgeBloodGiftSnapshot.QUERY:
		if _query_ticket == null or _query_ticket.request_id() != id: return
		_query_ticket = null
	elif operation == RocoEdgeBloodGiftSnapshot.AWAKEN or operation == RocoEdgeBloodGiftSnapshot.EQUIP:
		if _mutation_ticket == null or _mutation_ticket.request_id() != id: return
		_mutation_ticket = null
		# Reconciliation failures may follow a committed mutation. Require a fresh
		# read before enabling another material-consuming action.
		_choices = null
	else:
		return
	if _view.chooser.visible:
		_view.status.text = "%s（%s）" % [error.message(), error.code()]
		_render_choices()


func _render_choices() -> void:
	for index in range(OPTION_COUNT):
		var absolute := _page * OPTION_COUNT + index
		var shown := absolute < _option_count()
		var remove := absolute == 0
		var choice: RocoEdgeBloodGiftOption = _option_at(absolute)
		var slot := _view.options[index]
		slot.icon.visible = shown
		slot.name.visible = shown
		slot.button.visible = shown
		slot.selection.visible = shown
		slot.selection.modulate = Color.WHITE if _selected == absolute else Color(1, 1, 1, 0)
		if not shown:
			slot.icon.release_pending()
			continue
		var talent_type := 200 if remove else choice.talent_type()
		var definition: RocoEdgeCatalogTrait = null
		if not remove:
			definition = _catalog.bloodline(talent_type)
		slot.name.text = "取消血脉" if remove else (definition.name if not definition.name.is_empty() else "血脉 %d" % talent_type)
		slot.icon.load_key(RocoEdgeResourceKey.bloodline_icon(talent_type))
		var action := _choices.action_at(absolute)
		_show_activation(slot.icon, remove or choice.awakened())
		_show_face(index, FACE_NEEDED if action == Action.AWAKEN else FACE_EQUIPPED if action == Action.SELECTED else FACE_FREE)
		RocoEdgeOfficialTextureButton.set_disabled_state(slot.button, action == Action.SELECTED or _mutation_ticket != null or _blood_gift_busy())
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.previous, _blood_gift_busy() or _page == 0)
	RocoEdgeOfficialTextureButton.set_disabled_state(_view.next, _blood_gift_busy() or (_page + 1) * OPTION_COUNT >= _option_count())
	if _option_count() > 0: _describe(clampi(_selected - _page * OPTION_COUNT, 0, OPTION_COUNT - 1))
	else:
		_view.description.text = ""
		_show_materials([])


const GRAY_MATERIAL: ShaderMaterial = preload("res://Assets/Shaders/combat_inspector_cell_state_gray.tres")


## The archive bakes the three looks an option button can wear as sibling layers;
## this only reveals the one the option's state calls for.
func _show_activation(icon: RocoEdgeOfficialRemoteImage, awakened: bool) -> void:
	icon.material = null if awakened else GRAY_MATERIAL


func _show_face(index: int, face: int) -> void:
	for other in range(FACE_COUNT):
		(_view.options[index].button.content.get_node("Frame%d" % other) as TextureRect).visible = other == face


func _select_input(event: InputEvent, index: int) -> void:
	if _view.chooser.visible and _choices_ready and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_describe(index)
		get_viewport().set_input_as_handled()


func _describe(local_index: int) -> void:
	var absolute := _page * OPTION_COUNT + local_index
	if absolute < 0 or absolute >= _option_count(): return
	_selected = absolute
	for index in range(OPTION_COUNT):
		_view.options[index].selection.modulate = Color.WHITE if index == local_index else Color(1, 1, 1, 0)
	if absolute == 0:
		_view.description.text = "取消当前穿戴的血脉天赋。"
		_show_materials([])
		return
	var option := _option_at(absolute)
	var definition := _catalog.bloodline(option.talent_type())
	var name := definition.name if not definition.name.is_empty() else "血脉 %d" % option.talent_type()
	_view.description.text = "%s\n%s" % [name, definition.description]
	_view.description.tooltip_text = _view.description.text
	var requirements: Array[RocoEdgeBloodGiftRequirement] = option.required_items()
	_show_materials(requirements)


func _show_materials(requirements: Array[RocoEdgeBloodGiftRequirement]) -> void:
	_view.materials.visible = not requirements.is_empty()
	_view.material_hover.hide_tip()
	_view.materials_title.text = MATERIAL_TITLE
	if requirements.size() > _view.material_rows.size():
		_view.status.text = "觉醒材料超过场景容量，请更新客户端。"
		for row in _view.material_rows:
			row.root.hide()
			row.icon.release_pending()
		_view.materials_scroll.hide()
		return
	_view.materials_scroll.visible = not requirements.is_empty()
	_view.materials_scroll.scroll_vertical = 0
	for index in range(MATERIAL_ROWS):
		var row := _view.material_rows[index]
		row.root.visible = index < requirements.size()
		if not row.root.visible:
			row.icon.release_pending()
			continue
		var material := requirements[index]
		var item := material.definition()
		row.icon.load_key(RocoEdgeResourceKey.item_icon(material.item_id()))
		row.name.text = str(item.name()) if item != null else "未收录物品 #%d" % material.item_id()
		var count := row.count
		count.text = "%d/%d" % [material.count(), material.need()]
		count.add_theme_color_override("font_color", Color("168d48") if material.satisfied() else Color("b54a27"))
		_view.material_hover.set_item(row.root, str(row.name.text), str(item.description()) if item != null else "官方物品目录暂未包含该物品。")


func _choose(local_index: int) -> void:
	if not _view.chooser.visible or not _choices_ready or _mutation_ticket != null or _blood_gift_busy() or _pet_snapshot() == null: return
	var absolute := _page * OPTION_COUNT + local_index
	if absolute < 0 or absolute >= _option_count(): return
	_describe(local_index)
	var action := _choices.action_at(absolute)
	if action == Action.SELECTED: return
	if action == Action.REMOVE or action == Action.EQUIP:
		_view.status.text = "正在更新血脉…"
		var blood_index := REMOVE_BLOOD_INDEX if action == Action.REMOVE else _option_at(absolute).blood_index()
		var admission: RocoEdgeRequestAdmission = _host.pet_equip_blood_gift_ticket(_pet_snapshot().bag_index(), blood_index)
		_mutation_ticket = admission.ticket()
		if _mutation_ticket == null: _view.status.text = _admission_message(admission, "更新血脉")
		_render_choices()
		return
	var option := _option_at(absolute)
	if option.required_items().size() > _view.material_rows.size():
		_view.status.text = "觉醒材料超过场景容量，请更新客户端。"
		return
	var check: RefCounted = option.validate_awaken()
	if not bool(check.accepted()):
		_view.status.text = String(check.message())
		return
	_pending_awaken = option
	_view.confirmation.dialog_text = "确定觉醒 %s 吗？" % _view.options[local_index].name.text
	_view.confirmation.popup_centered()


func _confirm_awaken() -> void:
	if _pending_awaken == null or _pet_snapshot() == null or _mutation_ticket != null or _blood_gift_busy(): return
	_view.status.text = "正在觉醒血脉…"
	var admission: RocoEdgeRequestAdmission = _host.pet_awaken_blood_gift_ticket(_pet_snapshot().bag_index(), _pending_awaken.blood_index())
	_mutation_ticket = admission.ticket()
	if _mutation_ticket == null: _view.status.text = _admission_message(admission, "觉醒血脉")
	_pending_awaken = null
	_render_choices()


func _change_page(direction: int) -> void:
	if not _view.chooser.visible or not _choices_ready:
		return
	var page := clampi(_page + direction, 0, maxi(0, (_option_count() - 1) / OPTION_COUNT))
	_selected = page * OPTION_COUNT
	_render_choices()


func _dismiss() -> void:
	if _view != null: _view.tooltip_close.stop()
	if _view.material_hover != null: _view.material_hover.hide_tip()
	if _view.tooltip != null: _view.tooltip.visible = false
	if _view.chooser != null: _view.chooser.visible = false
	if _view.confirmation != null: _view.confirmation.hide()
	_pending_awaken = null
	_choices = null
	_query_ticket = null
	_mutation_ticket = null
	for option in _view.options:
		option.icon.release_pending()
	for row in _view.material_rows: row.icon.release_pending()
	if _view.badge != null:
		_view.badge.reset_feedback()


func close_transient_ui() -> void:
	_dismiss()


## The chooser and its awaken confirmation are the only layers this panel puts above
## the bag; the badge and tooltip belong to the card and are not worth a back press.
func has_transient_ui() -> bool:
	return _view != null and (_view.chooser.visible or _view.confirmation.visible)


func _option_count() -> int:
	return _choices.count() if _choices != null else 0


func _option_at(absolute: int) -> RocoEdgeBloodGiftOption:
	return _choices.at(absolute) if _choices != null else null


func _unhandled_key_input(event: InputEvent) -> void:
	if _view.chooser.visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_dismiss()
		get_viewport().set_input_as_handled()
