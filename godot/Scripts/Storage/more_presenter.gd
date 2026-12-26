extends RefCounted
class_name RocoEdgeOfficialStorageMorePresenter


## Fills the "更多" panel from the current selection. Selection, detail and combat
## attributes are read through callables so the root keeps its fixture seams.
var _view: RocoEdgeOfficialStorageSceneBindings.More
var _catalog: Callable
var _selected: Callable
var _detail_for: Callable
var _combat_attributes: Callable
var _storage_mode: Callable
var _error_text: Callable
var _detail_error: Callable


func _init(
	view: RocoEdgeOfficialStorageSceneBindings.More,
	catalog: Callable,
	selected: Callable,
	detail_for: Callable,
	combat_attributes: Callable,
	storage_mode: Callable,
	error_text: Callable,
	detail_error: Callable
) -> void:
	_view = view
	_catalog = catalog
	_selected = selected
	_detail_for = detail_for
	_combat_attributes = combat_attributes
	_storage_mode = storage_mode
	_error_text = error_text
	_detail_error = detail_error


func set_text(label: Label, value: String) -> void:
	if label == null:
		return
	label.text = value
	# The three compact bonus rows shrink rather than overlap the captions beside them; the
	# client's own bounds. The fourth bonus row has its own wider slot and is left alone.
	var compact := label == _view.fields.hit \
		or label == _view.fields.dodge \
		or label == _view.fields.critical
	if compact:
		var font := label.get_theme_font("font")
		var font_size := 24
		while font_size > 10 and font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x + 2 > label.size.x:
			font_size -= 1
		label.add_theme_font_size_override("font_size", font_size)
		label.tooltip_text = value
	if label == _view.fields.description or label == _view.fields.hobby:
		label.tooltip_text = value


func render_static(species_id: int) -> void:
	var catalog: RocoEdgeOfficialCatalog = _catalog.call()
	var definition := catalog.pet(species_id)
	var details := definition.details
	var fields := _view.fields
	set_text(fields.id, str(species_id) if species_id > 0 else "")
	set_text(fields.height, details.height if not details.height.is_empty() else "—")
	set_text(fields.weight, details.weight if not details.weight.is_empty() else "—")
	set_text(fields.color, details.color if not details.color.is_empty() else "—")
	set_text(fields.description, details.description)
	set_text(fields.hobby, details.hobby)
	var base := details.base_stats
	set_text(fields.base_hp, str(int(base.hp)) if base.present else "—")
	set_text(fields.base_speed, str(int(base.speed)) if base.present else "—")
	set_text(fields.base_attack, str(int(base.attack)) if base.present else "—")
	set_text(fields.base_defense, str(int(base.defense)) if base.present else "—")
	set_text(fields.base_magic_attack, str(int(base.magic_attack)) if base.present else "—")
	set_text(fields.base_magic_defense, str(int(base.magic_defense)) if base.present else "—")


func render_panel() -> void:
	if not _view.panel.visible:
		return
	var selected: RocoEdgeOfficialStorageRoster.Row = _selected.call()
	_view.skill_cards.show_pet(null)
	_view.status.text = ""
	_view.fields.clear_values()
	if selected == null:
		_view.status.text = "请选择宠物"
		return
	render_static(selected.identity.id)
	var detail: RocoEdgeSpirit = _detail_for.call(selected)
	if detail == null:
		_view.status.text = (
			"云仓暂无完整详情"
			if int(_storage_mode.call()) == 2
			else str(_error_text.call())
			if bool(_detail_error.call())
			else "正在读取宠物详情…"
		)
		return
	_view.skill_cards.show_pet(detail)
	var fields := _view.fields
	set_text(fields.hp, str(detail.max_hp()))
	set_text(fields.sp, str(detail.sp()))
	set_text(fields.attack, str(detail.pa()))
	set_text(fields.defense, str(detail.pd()))
	set_text(fields.magic_attack, str(detail.ma()))
	set_text(fields.magic_defense, str(detail.md()))
	# 战斗四项的加成由宿主按宠物算好，这里只把它们摆到对应的行上。
	for attribute: RocoEdgeCombatAttribute in _combat_attributes.call(detail.id(), detail.caught_time()):
		var kind: int = int(attribute.kind())
		match kind:
			RocoEdgeEquipmentAttribute.ACCURACY: set_text(fields.hit, str(attribute.text()))
			RocoEdgeEquipmentAttribute.EVASION: set_text(fields.dodge, str(attribute.text()))
			RocoEdgeEquipmentAttribute.CRITICAL: set_text(fields.critical, str(attribute.text()))
			RocoEdgeEquipmentAttribute.CRITICAL_RESISTANCE: set_text(fields.critical_resist, str(attribute.text()))
			_:
				push_warning("Unknown combat attribute row %d" % kind)
	var talents := detail.talents()
	set_text(fields.innate_hp, str(talents.hp()))
	set_text(fields.innate_attack, str(talents.attack()))
	set_text(fields.innate_defense, str(talents.defense()))
	set_text(fields.innate_magic_attack, str(talents.magic_attack()))
	set_text(fields.innate_magic_defense, str(talents.magic_defense()))
	set_text(fields.innate_speed, str(talents.speed()))
