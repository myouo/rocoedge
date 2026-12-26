extends Control
class_name RocoEdgeBagTrainingPanel

signal activity_changed

# The official propertiesDetailUI is authored in BagTrainingPanel.tscn.
# Budget policy and all mutations belong to the shared runtime/domain.
var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _pet: RocoEdgeSpirit
var _pet_name := "当前宠物"
var _state: RocoEdgeSpiritTrainingState
var _draft := RocoEdgeEffortValues.new()
var _rendering := false
var _preview_error_shown := false
var _rows: Array[StatRow] = []
@onready var _status: Label = $Status
@onready var _confirm: RocoEdgeOfficialTextureButton = $saveChangeBtn
@onready var _forget: RocoEdgeOfficialTextureButton = $forgetBtn


## One trained statistic: the six nodes the panel writes for it, its server row index and the
## draft field it feeds. The archive numbers the nodes per statistic; this record is the unit
## the rest of the panel loops over.
class StatRow:
	var index: int
	var value_field: String
	var input: LineEdit
	var slider: HSlider
	var stat_label: Label
	var effort_label: Label
	var target_128: Button
	var target_252: Button
	func _init(stat_index: int, field: String, edit: LineEdit, control: HSlider, value_label: Label, allocated_label: Label, first_target: Button, second_target: Button) -> void:
		index = stat_index
		value_field = field
		input = edit
		slider = control
		stat_label = value_label
		effort_label = allocated_label
		target_128 = first_target
		target_252 = second_target


func _stat_row(index: int, node_name: String, value_field: String) -> StatRow:
	return StatRow.new(index, value_field,
		get_node("EffortInput%d" % index) as LineEdit,
		get_node("EffortSlider%d" % index) as HSlider,
		get_node(node_name + "Text") as Label,
		get_node("Strive" + node_name + "Text") as Label,
		get_node("EffortTarget%d_128" % index) as Button,
		get_node("EffortTarget%d_252" % index) as Button)


func _ready() -> void:
	_rows = [
		_stat_row(0, "Energy", "hp"),
		_stat_row(1, "PhysicalAttack", "pa"),
		_stat_row(2, "PhysicalDefense", "pd"),
		_stat_row(3, "MagicAttack", "ma"),
		_stat_row(4, "MagicDefense", "md"),
		_stat_row(5, "Speed", "sp"),
	]
	for row in _rows:
		row.input.text_changed.connect(_on_input_changed)
		row.slider.value_changed.connect(_on_slider_changed.bind(row))
		row.target_128.pressed.connect(_set_target.bind(row, 128))
		row.target_252.pressed.connect(_set_target.bind(row, 252))
		(get_node("btn_%d" % row.index) as BaseButton).pressed.connect(_change.bind(row, 1))
		(get_node("btnm_%d" % row.index) as BaseButton).pressed.connect(_change.bind(row, -1))
	$closeBtn.pressed.connect(close)
	_confirm.pressed.connect(_submit)
	_forget.pressed.connect(_try_forget)
	$ForgetConfirmation.confirmed.connect(_forget_confirmed)
	$explainBtn.pressed.connect(func() -> void: $TrainingHelp.show())
	$TrainingHelp/Close.pressed.connect(func() -> void: $TrainingHelp.hide())
	$Blocker.gui_input.connect(_on_outside)
	_render()

func bind(host: Variant) -> void:
	close()
	_binding.disconnect_all()
	_host = host
	if _host == null:
		return
	_binding.connect_to(_host, &"pet_training_ready", _on_ready, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"pet_command_failed", _on_failed, CONNECT_DEFERRED)
	_binding.connect_to(_host, &"pet_state_changed", _render, CONNECT_DEFERRED)

func sync_pet(pet: RocoEdgeSpirit) -> void:
	if visible and (pet == null or _pet == null or pet.id() != _pet.id() or pet.caught_time() != _pet.caught_time() or pet.bag_index() != _pet.bag_index()): close()

func open(pet: RocoEdgeSpirit, pet_name := "当前宠物") -> void:
	if pet == null or _host == null: return
	_pet = pet
	_pet_name = pet_name
	_state = null
	visible = true
	_status.text = "正在读取培养状态…"
	_render()
	if not _host.pet_query_training(pet.id(), pet.caught_time(), pet.bag_index()):
		_status.text = "当前无法读取培养状态。"
	else:
		activity_changed.emit()

func close() -> void:
	visible = false
	_state = null
	_pet = null
	$ForgetConfirmation.hide()
	$ForgetUnavailable.hide()
	$TrainingHelp.hide()

func _busy() -> bool:
	if _host == null: return false
	for operation: int in [RocoEdgeRequestOperation.EFFORT_CONTEXT, RocoEdgeRequestOperation.EFFORT_ALLOCATE, RocoEdgeRequestOperation.EFFORT_RESET]:
		if _host.pending_operation(operation): return true
	return false

func _matches(state: RocoEdgeSpiritTrainingState) -> bool:
	return _pet != null and state.spirit_id() == _pet.id() and state.caught_time() == _pet.caught_time() and state.position() == _pet.bag_index()

func _on_ready(_id: int, _operation: int, state: RocoEdgeSpiritTrainingState) -> void:
	if not visible or not _matches(state): return
	_state = state
	_rendering = true
	for row in state.rows():
		_rows[row.index()].input.text = str(row.effort())
	_rendering = false
	_status.text = ""
	_render()

func _on_failed(_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	var message := error.message()
	if not visible or operation not in [RocoEdgeRequestOperation.EFFORT_CONTEXT, RocoEdgeRequestOperation.EFFORT_ALLOCATE, RocoEdgeRequestOperation.EFFORT_RESET]: return
	_status.text = message
	_render()

func _on_input_changed(_text: String) -> void:
	if not _rendering: _render()

func _on_slider_changed(value: float, row: StatRow) -> void:
	if _rendering: return
	row.input.text = str(int(value))
	_render()

func _read_draft() -> bool:
	for row in _rows:
		if not row.input.text.is_valid_int(): return false
		_draft.set(row.value_field, int(row.input.text))
	return true

func _render() -> void:
	if _confirm == null or not visible: return
	var available := _state != null and not _busy()
	RocoEdgeOfficialTextureButton.set_disabled_state(_confirm, true)
	RocoEdgeOfficialTextureButton.set_disabled_state(_forget, true)
	for row in _rows:
		row.input.editable = available
		row.slider.editable = available
		row.target_128.disabled = true
		row.target_252.disabled = true
		RocoEdgeOfficialTextureButton.set_disabled_state(get_node("btn_%d" % row.index), not available)
		RocoEdgeOfficialTextureButton.set_disabled_state(get_node("btnm_%d" % row.index), not available)
	if _state == null: return
	for row in _state.rows():
		_rows[row.index()].stat_label.text = str(row.value())
		_rows[row.index()].effort_label.text = str(row.effort())
	if not _read_draft():
		_status.text = "请输入整数努力值。"
		return
	var preview := _state.preview(_draft)
	$allEnergyText.text = str(preview.total())
	$txt_surplus.text = str(preview.remaining())
	_rendering = true
	for row in _state.rows():
		var trained := _rows[row.index()]
		trained.slider.min_value = row.effort()
		trained.slider.max_value = preview.maximum(row.index())
		trained.slider.set_value_no_signal(_draft.get(trained.value_field))
		trained.target_128.disabled = not available or row.effort() > 128 or preview.maximum(row.index()) < 128
		trained.target_252.disabled = not available or row.effort() > 252 or preview.maximum(row.index()) < 252
	_rendering = false
	RocoEdgeOfficialTextureButton.set_disabled_state(_confirm, not available or not preview.can_submit())
	RocoEdgeOfficialTextureButton.set_disabled_state(_forget, not available or _state.rows().all(func(row: RocoEdgeSpiritTrainingRow) -> bool: return row.effort() == 0))
	if available and not preview.can_submit():
		_status.text = str(preview.message())
		_preview_error_shown = true
	elif available and _preview_error_shown:
		_status.text = ""
		_preview_error_shown = false

func _change(row: StatRow, direction: int) -> void:
	if _busy() or _state == null or not _read_draft(): return
	var preview := _state.preview(_draft)
	row.input.text = str(clampi(int(row.input.text) + direction, int(row.slider.min_value), int(preview.maximum(row.index))))
	_render()

func _set_target(row: StatRow, target: int) -> void:
	if _busy() or _state == null or not _read_draft(): return
	var preview := _state.preview(_draft)
	if target < int(row.slider.min_value) or target > preview.maximum(row.index): return
	row.input.text = str(target)
	_render()

func _submit() -> void:
	if _confirm.disabled or _pet == null or not _read_draft(): return
	_status.text = "正在分配努力值…"
	if not _host.pet_allocate_effort(_pet.id(), _pet.caught_time(), _pet.bag_index(), _draft):
		_status.text = "培养请求未能提交。"
	else:
		activity_changed.emit()
	_render()

func _try_forget() -> void:
	if _busy() or _state == null: return
	if _state.forget_item_count() == 0:
		$ForgetUnavailable.open_message("", "没有遗忘果实，无法遗忘已分配努力值！")
		return
	$ForgetConfirmation.open_message("", "确定消耗1个遗忘果实，遗忘【%s】已分配的努力值吗？" % _pet_name, true)

func _forget_confirmed() -> void:
	if _pet == null or _busy(): return
	_status.text = "正在遗忘努力值…"
	if not _host.pet_reset_effort(_pet.id(), _pet.caught_time(), _pet.bag_index()):
		_status.text = "遗忘请求未能提交。"
	else:
		activity_changed.emit()
	_render()

func _on_outside(event: InputEvent) -> void:
	if $TrainingHelp.visible or $ForgetConfirmation.visible or $ForgetUnavailable.visible: return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and not Rect2(360,164.5,880,571).has_point(event.position): close()

func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		if $TrainingHelp.visible: $TrainingHelp.hide()
		elif $ForgetConfirmation.visible: $ForgetConfirmation.close()
		elif $ForgetUnavailable.visible: $ForgetUnavailable.close()
		else: close()
		get_viewport().set_input_as_handled()

func _exit_tree() -> void:
	bind(null)
