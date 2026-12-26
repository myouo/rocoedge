extends Control
class_name RocoEdgeBagCompactStatsPanel

## The equipment detail column. Scenes/BagCompactStatsPanel.tscn owns the rows and
## carries each readout's archive binding key; this only fills them per pet.

## The column's readouts, under the stat each one shows. The archive's binding keys were
## dictionary keys and the combat rows went through a second `key -> node` map; a render
## now writes the field it means.
class Fields:
	var hp: RichTextLabel
	var physical_attack: RichTextLabel
	var physical_defense: RichTextLabel
	var magic_attack: RichTextLabel
	var magic_defense: RichTextLabel
	var speed: RichTextLabel
	var hit: RichTextLabel
	var dodge: RichTextLabel
	var critical: RichTextLabel
	var critical_resist: RichTextLabel
	var innate_hp: Label
	var innate_attack: Label
	var innate_defense: Label
	var innate_magic_attack: Label
	var innate_magic_defense: Label
	var innate_speed: Label

	func labels() -> Array[Label]:
		return [innate_hp, innate_attack, innate_defense, innate_magic_attack, innate_magic_defense, innate_speed]

	func attributes() -> Array[RichTextLabel]:
		return [hp, physical_attack, physical_defense, magic_attack, magic_defense, speed, hit, dodge, critical, critical_resist]


var _pet: RocoEdgeSpirit
@onready var _fields := _bound_fields()


func _bound_fields() -> Fields:
	var fields := Fields.new()
	for child: Node in get_children():
		var key := str(child.get_meta("binding", ""))
		if key.is_empty() or not (child is Label or child is RichTextLabel):
			continue
		match key:
			"hpText": fields.hp = child as RichTextLabel
			"paText": fields.physical_attack = child as RichTextLabel
			"pdText": fields.physical_defense = child as RichTextLabel
			"maText": fields.magic_attack = child as RichTextLabel
			"mdText": fields.magic_defense = child as RichTextLabel
			"spText": fields.speed = child as RichTextLabel
			"hitText": fields.hit = child as RichTextLabel
			"dodgeText": fields.dodge = child as RichTextLabel
			"critText": fields.critical = child as RichTextLabel
			"dcritText": fields.critical_resist = child as RichTextLabel
			"talentedEnergyText": fields.innate_hp = child as Label
			"talentedPhysicalAttackText": fields.innate_attack = child as Label
			"talentedPhysicalDefenseText": fields.innate_defense = child as Label
			"talentedMagicAttackText": fields.innate_magic_attack = child as Label
			"talentedMagicDefenseText": fields.innate_magic_defense = child as Label
			"talentedSpeedText": fields.innate_speed = child as Label
	return fields


func show_pet(pet: RocoEdgeSpirit, equipment: Array[RocoEdgePetEquipment]) -> void:
	_pet = pet
	_render(equipment)


func _render(equipment: Array[RocoEdgePetEquipment]) -> void:
	var fields := _fields
	for label: Label in fields.labels(): label.text = ""
	for label: RichTextLabel in fields.attributes():
		label.text = ""
		label.tooltip_text = ""
	if _pet == null: return
	var talents := _pet.talents()
	fields.innate_hp.text = str(talents.hp())
	fields.innate_attack.text = str(talents.attack())
	fields.innate_defense.text = str(talents.defense())
	fields.innate_magic_attack.text = str(talents.magic_attack())
	fields.innate_magic_defense.text = str(talents.magic_defense())
	fields.innate_speed.text = str(talents.speed())
	for attribute: RocoEdgeCombatAttribute in _pet.equipment_attributes(equipment):
		var field: RichTextLabel = _attribute_field(int(attribute.kind()))
		if field != null:
			RocoEdgeBagAttributePresenter.render(attribute, field)


func _attribute_field(kind: int) -> RichTextLabel:
	match kind:
		RocoEdgeEquipmentAttribute.ENERGY: return _fields.hp
		RocoEdgeEquipmentAttribute.PHYSICAL_ATTACK: return _fields.physical_attack
		RocoEdgeEquipmentAttribute.PHYSICAL_DEFENSE: return _fields.physical_defense
		RocoEdgeEquipmentAttribute.MAGIC_ATTACK: return _fields.magic_attack
		RocoEdgeEquipmentAttribute.MAGIC_DEFENSE: return _fields.magic_defense
		RocoEdgeEquipmentAttribute.SPEED: return _fields.speed
		RocoEdgeEquipmentAttribute.ACCURACY: return _fields.hit
		RocoEdgeEquipmentAttribute.EVASION: return _fields.dodge
		RocoEdgeEquipmentAttribute.CRITICAL: return _fields.critical
		RocoEdgeEquipmentAttribute.CRITICAL_RESISTANCE: return _fields.critical_resist
	push_warning("Unknown equipment attribute row %d" % kind)
	return null
