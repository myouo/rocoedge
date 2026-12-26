extends Control
class_name RocoEdgeBagAttributesPanel

signal training_requested
signal intimacy_requested(pet: RocoEdgeSpirit)
signal fix_temper_requested(pet: RocoEdgeSpirit)

## The identity table on the bag's Info tab. Scenes/BagAttributesPanel.tscn owns
## every row, the effort-training button, and the sex and intimacy badges; this fills the
## bound rows per pet and decides which badge of each archive set is showing.
##
# The archive keys the intimacy badges by kind; the script shows at most one and
# falls back to the in-progress frame for kinds it does not paint.
const INTIMACY_NODES := {
	RocoEdgeSpirit.IN_PROGRESS: "IntimacyProgress", RocoEdgeSpirit.CLOSE: "IntimacyClose",
	RocoEdgeSpirit.NEVER_LEAVE: "IntimacyNeverLeave",
	RocoEdgeSpirit.INSEPARABLE: "IntimacyInseparable",
	RocoEdgeSpirit.SOULMATE: "IntimacySoulmate", RocoEdgeSpirit.FRIENDLY: "IntimacyFriendly",
}
const RULES = preload("res://Scripts/Bag/rules.gd")


## Every readout of the table, under the name of the stat it shows. The archive's binding
## keys used to be dictionary keys whose `Origin.Stat` strings were split back apart at
## render time; each fixed column now has its own member.
class Fields:
	var level: Label
	var temperament: Label
	var experience: Label
	var hit: RichTextLabel
	var dodge: RichTextLabel
	var critical: RichTextLabel
	var critical_resist: RichTextLabel
	var stats_hp: RichTextLabel
	var stats_attack: RichTextLabel
	var stats_defense: RichTextLabel
	var stats_magic_attack: RichTextLabel
	var stats_magic_defense: RichTextLabel
	var stats_speed: RichTextLabel
	var innate_hp: Label
	var innate_attack: Label
	var innate_defense: Label
	var innate_magic_attack: Label
	var innate_magic_defense: Label
	var innate_speed: Label
	var effort_hp: Label
	var effort_attack: Label
	var effort_defense: Label
	var effort_magic_attack: Label
	var effort_magic_defense: Label
	var effort_speed: Label

	func labels() -> Array[Label]:
		return [
			level, temperament, experience,
			innate_hp, innate_attack, innate_defense, innate_magic_attack, innate_magic_defense, innate_speed,
			effort_hp, effort_attack, effort_defense, effort_magic_attack, effort_magic_defense, effort_speed,
		]

	func attributes() -> Array[RichTextLabel]:
		return [
			stats_hp, stats_attack, stats_defense, stats_magic_attack, stats_magic_defense, stats_speed,
			hit, dodge, critical, critical_resist,
		]


var _pet: RocoEdgeSpirit
var _busy := false
var _table_visible := true
var _catalog: RocoEdgeOfficialCatalog
@onready var _fields := _bound_fields()
@onready var _table: Array[CanvasItem] = [
	$ExperienceBackground, $PetExperienceBar, $Attributes, $TrainEffort,
]
@onready var _types: Array[TextureRect] = [$PetElement0 as TextureRect, $PetElement1 as TextureRect]
@onready var _experience: TextureProgressBar = $PetExperienceBar
@onready var _training: RocoEdgeOfficialTextureButton = $TrainEffort
@onready var _fix_temper: RocoEdgeOfficialTextureButton = $FixTemper
@onready var _fix_temper_badge: TextureRect = $FixTemperVip
@onready var _sex: Control = $PetSex
@onready var _intimacy: Control = $PetIntimacy
@onready var _intimacy_value: Label = $PetIntimacy/PetIntimacyValue
@onready var _intimacy_hit: TextureButton = $PetIntimacy/IntimacyHit
var _fix_temper_available := false

func _ready() -> void:
	_training.pressed.connect(func() -> void: training_requested.emit())
	_fix_temper.pressed.connect(_on_fix_temper_pressed)
	_intimacy_hit.pressed.connect(_on_intimacy_pressed)
	_apply_fix_temper_visibility()


func _on_fix_temper_pressed() -> void:
	if _pet != null and _fix_temper_available:
		fix_temper_requested.emit(_pet)


## The bag owns the VIP and restricted-species facts; this panel only reflects
## the resulting availability on the authored entry.
func set_fix_temper_available(value: bool) -> void:
	_fix_temper_available = value
	_apply_fix_temper_visibility()


func _apply_fix_temper_visibility() -> void:
	# The entry belongs to the Info tab's identity table; other bag tabs keep
	# the panel mounted but hide the table, so it must follow that visibility.
	var shown := _table_visible and _fix_temper_available and _pet != null
	if _fix_temper != null:
		_fix_temper.visible = shown
		RocoEdgeOfficialTextureButton.set_disabled_state(_fix_temper, not shown)
	if _fix_temper_badge != null:
		_fix_temper_badge.visible = shown


func _on_intimacy_pressed() -> void:
	if _pet != null:
		intimacy_requested.emit(_pet)


func _bound_fields() -> Fields:
	var fields := Fields.new()
	for node: Node in $Attributes.get_children():
		var key := str(node.get_meta("binding", ""))
		if key.is_empty() or key.ends_with("Caption") or not (node is Label or node is RichTextLabel):
			continue
		match key:
			"Level": fields.level = node as Label
			"Temperament": fields.temperament = node as Label
			"Experience": fields.experience = node as Label
			"Hit": fields.hit = node as RichTextLabel
			"Dodge": fields.dodge = node as RichTextLabel
			"Critical": fields.critical = node as RichTextLabel
			"CriticalResist": fields.critical_resist = node as RichTextLabel
			"Stats.Hp": fields.stats_hp = node as RichTextLabel
			"Stats.Attack": fields.stats_attack = node as RichTextLabel
			"Stats.Defense": fields.stats_defense = node as RichTextLabel
			"Stats.MagicAttack": fields.stats_magic_attack = node as RichTextLabel
			"Stats.MagicDefense": fields.stats_magic_defense = node as RichTextLabel
			"Stats.Speed": fields.stats_speed = node as RichTextLabel
			"Innate.Hp": fields.innate_hp = node as Label
			"Innate.Attack": fields.innate_attack = node as Label
			"Innate.Defense": fields.innate_defense = node as Label
			"Innate.MagicAttack": fields.innate_magic_attack = node as Label
			"Innate.MagicDefense": fields.innate_magic_defense = node as Label
			"Innate.Speed": fields.innate_speed = node as Label
			"Effort.Hp": fields.effort_hp = node as Label
			"Effort.Attack": fields.effort_attack = node as Label
			"Effort.Defense": fields.effort_defense = node as Label
			"Effort.MagicAttack": fields.effort_magic_attack = node as Label
			"Effort.MagicDefense": fields.effort_magic_defense = node as Label
			"Effort.Speed": fields.effort_speed = node as Label
	return fields


func set_catalog(catalog: RocoEdgeOfficialCatalog) -> void:
	_catalog = catalog


func show_pet(pet: RocoEdgeSpirit, equipment: Array[RocoEdgePetEquipment]) -> void:
	_pet = pet
	_render(equipment)
	_apply_fix_temper_visibility()


func set_busy(value: bool) -> void:
	_busy = value
	if _training != null:
		RocoEdgeOfficialTextureButton.set_disabled_state(_training, _busy or _pet == null)


func set_table_visible(value: bool) -> void:
	_table_visible = value
	for item in _table:
		item.visible = value
	_apply_fix_temper_visibility()


func _render(equipment: Array[RocoEdgePetEquipment]) -> void:
	var fields := _fields
	if _pet == null:
		for label: Label in fields.labels():
			label.text = ""
		for label: RichTextLabel in fields.attributes():
			label.text = ""
			label.tooltip_text = ""
		_experience.value = 0
		_clear_sex()
		_clear_intimacy()
		_intimacy_value.text = ""
		_render_elements()
		RocoEdgeOfficialTextureButton.set_disabled_state(_training, _busy or _pet == null)
		return
	fields.level.text = "Lv.%d" % _pet.level()
	fields.temperament.text = _temperament_label(_pet.temper())
	_render_experience(fields.experience)
	var talents := _pet.talents()
	fields.innate_hp.text = str(talents.hp())
	fields.innate_attack.text = str(talents.attack())
	fields.innate_defense.text = str(talents.defense())
	fields.innate_magic_attack.text = str(talents.magic_attack())
	fields.innate_magic_defense.text = str(talents.magic_defense())
	fields.innate_speed.text = str(talents.speed())
	var efforts := _pet.efforts()
	fields.effort_hp.text = str(efforts.hp())
	fields.effort_attack.text = str(efforts.attack())
	fields.effort_defense.text = str(efforts.defense())
	fields.effort_magic_attack.text = str(efforts.magic_attack())
	fields.effort_magic_defense.text = str(efforts.magic_defense())
	fields.effort_speed.text = str(efforts.speed())
	for attribute: RocoEdgeCombatAttribute in _pet.equipment_attributes(equipment):
		var field: RichTextLabel = _attribute_field(int(attribute.kind()))
		if field != null:
			RocoEdgeBagAttributePresenter.render(attribute, field)
	var sex := int(_pet.sex())
	_show_sex(sex)
	match sex:
		RocoEdgeSpiritSex.MALE: _sex.tooltip_text = "雄性"
		RocoEdgeSpiritSex.FEMALE: _sex.tooltip_text = "雌性"
		_:
			push_error("Unknown spirit sex %d" % sex)
			_sex.tooltip_text = "未识别的性别"
	_show_intimacy(int(_pet.intimacy_kind()))
	_render_elements()
	RocoEdgeOfficialTextureButton.set_disabled_state(_training, _busy or _pet == null)


func _attribute_field(kind: int) -> RichTextLabel:
	match kind:
		RocoEdgeEquipmentAttribute.ENERGY: return _fields.stats_hp
		RocoEdgeEquipmentAttribute.PHYSICAL_ATTACK: return _fields.stats_attack
		RocoEdgeEquipmentAttribute.PHYSICAL_DEFENSE: return _fields.stats_defense
		RocoEdgeEquipmentAttribute.MAGIC_ATTACK: return _fields.stats_magic_attack
		RocoEdgeEquipmentAttribute.MAGIC_DEFENSE: return _fields.stats_magic_defense
		RocoEdgeEquipmentAttribute.SPEED: return _fields.stats_speed
		RocoEdgeEquipmentAttribute.ACCURACY: return _fields.hit
		RocoEdgeEquipmentAttribute.EVASION: return _fields.dodge
		RocoEdgeEquipmentAttribute.CRITICAL: return _fields.critical
		RocoEdgeEquipmentAttribute.CRITICAL_RESISTANCE: return _fields.critical_resist
	push_warning("Unknown equipment attribute row %d" % kind)
	return null


func _render_experience(label: Label) -> void:
	var level := _pet.level()
	var remaining := _pet.exp_to_next_level()
	var step := _catalog.experience_for_level(_pet.id(), level)
	if level >= 100:
		label.text = "已满级"
		_experience.value = 1
		label.tooltip_text = "已达到最高等级"
	elif step > 0 and remaining <= step:
		label.text = "%d/%d" % [step - remaining, step]
		_experience.value = 1.0 - float(remaining) / float(step)
		label.tooltip_text = "升级还需 %d 经验" % remaining
	else:
		label.text = "还需 %d" % remaining
		_experience.value = 0


func _show_sex(sex: int) -> void:
	$PetSex/SexMale.visible = sex == RocoEdgeSpiritSex.MALE
	$PetSex/SexFemale.visible = sex == RocoEdgeSpiritSex.FEMALE


func _clear_sex() -> void:
	$PetSex/SexMale.hide()
	$PetSex/SexFemale.hide()
	_sex.tooltip_text = ""


## The frame a kind paints; a kind the archive does not paint keeps the in-progress
## frame rather than borrowing a named relationship's badge.
static func intimacy_frame(kind: int) -> int:
	return kind if INTIMACY_NODES.has(kind) else RocoEdgeSpirit.IN_PROGRESS


## A partial closeness shows its number, an unmodeled relationship shows the same `?`
## the window uses for an identity it cannot name, and a completed one shows nothing.
static func intimacy_value_text(kind: int, value: int) -> String:
	if kind == RocoEdgeSpirit.IN_PROGRESS:
		return str(value)
	if kind == RocoEdgeSpirit.UNKNOWN:
		return "?"
	return ""


## A named relationship states its shared label; the partial and unmodeled kinds fall
## back to the closeness.
static func intimacy_tooltip(label: String, value: int) -> String:
	return RULES.intimacy_tooltip(label, value)


func _show_intimacy(kind: int) -> void:
	var shown := intimacy_frame(kind)
	for node_name: String in INTIMACY_NODES.values():
		(_intimacy.get_node(node_name) as TextureRect).visible = node_name == INTIMACY_NODES[shown]
	_intimacy_value.text = intimacy_value_text(kind, _pet.intimacy_value())
	_intimacy.tooltip_text = intimacy_tooltip(str(_pet.intimacy_label()), _pet.intimacy_value())
	_intimacy_hit.tooltip_text = _intimacy.tooltip_text
	_intimacy_hit.disabled = false


func _clear_intimacy() -> void:
	for node_name: String in INTIMACY_NODES.values():
		(_intimacy.get_node(node_name) as TextureRect).visible = false
	_intimacy.tooltip_text = ""
	_intimacy_hit.tooltip_text = ""
	_intimacy_hit.disabled = true


func _render_elements() -> void:
	var definition: RocoEdgeCatalogPet = _catalog.pet(_pet.id()) if _pet != null else RocoEdgeCatalogPet.empty()
	var elements: Array[int] = definition.elements
	for index in range(_types.size()):
		var element := elements[index] if index < elements.size() else 0
		_types[index].texture = RocoEdgeOfficialCatalog.element_icon(element)
		_types[index].position = Vector2(432.4, 56.8) if elements.size() == 1 or index == 1 else Vector2(362, 59.2)
		_types[index].size = Vector2(59.2, 50.4) if elements.size() == 1 or index == 1 else Vector2(56, 45.6)


func _temperament_label(id: int) -> String:
	return RULES.temperament_label(_catalog, id)
