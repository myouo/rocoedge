extends Control
class_name RocoEdgeBagSkillCards

## The four carried-skill cards. Scenes/BagSkillCards.tscn owns every card, its
## decorations and the tooltip bubble; this writes the text and frames the catalog
## supplies and moves the bubble next to whichever card is hovered.

const ATTACK_NAMES: Dictionary[int, String] = {1: "物理攻击", 2: "魔法攻击", 3: "变化技能"}

static func integer_stat(present: bool, value: int) -> String:
	return str(value) if present else "—"


## One card's own nodes. The archive draws four cards from the same sketch and numbers their
## children per card (`SkillPpBar0`, `SkillElement1`, ...); collecting them into a record makes
## the card the unit a caller paints rather than nine arrays indexed in step.
class Card:
	var background: TextureRect
	var name: Label
	var power: Label
	var speed: Label
	var pp: Label
	var pp_bar: TextureProgressBar
	var element: TextureRect
	var physical_damage: TextureRect
	var magic_damage: TextureRect
	var tooltip := ""


static func _card(
	background: TextureRect,
	name: Label,
	power: Label,
	speed: Label,
	pp: Label,
	pp_bar: TextureProgressBar,
	element: TextureRect,
	physical_damage: TextureRect,
	magic_damage: TextureRect
) -> Card:
	var card := Card.new()
	card.background = background
	card.name = name
	card.power = power
	card.speed = speed
	card.pp = pp
	card.pp_bar = pp_bar
	card.element = element
	card.physical_damage = physical_damage
	card.magic_damage = magic_damage
	return card


var _catalog: RocoEdgeOfficialCatalog

@onready var _cards: Array[Card] = [
	_card(
		$SkillCard0/img_bg, $SkillCard0/Name, $SkillCard0/Power, $SkillCard0/Speed,
		$SkillCard0/Pp, $SkillCard0/SkillPpBar0, $SkillCard0/SkillElement0,
		$SkillCard0/SkillDamage0Physical, $SkillCard0/SkillDamage0Magic
	),
	_card(
		$SkillCard1/img_bg, $SkillCard1/Name, $SkillCard1/Power, $SkillCard1/Speed,
		$SkillCard1/Pp, $SkillCard1/SkillPpBar1, $SkillCard1/SkillElement1,
		$SkillCard1/SkillDamage1Physical, $SkillCard1/SkillDamage1Magic
	),
	_card(
		$SkillCard2/img_bg, $SkillCard2/Name, $SkillCard2/Power, $SkillCard2/Speed,
		$SkillCard2/Pp, $SkillCard2/SkillPpBar2, $SkillCard2/SkillElement2,
		$SkillCard2/SkillDamage2Physical, $SkillCard2/SkillDamage2Magic
	),
	_card(
		$SkillCard3/img_bg, $SkillCard3/Name, $SkillCard3/Power, $SkillCard3/Speed,
		$SkillCard3/Pp, $SkillCard3/SkillPpBar3, $SkillCard3/SkillElement3,
		$SkillCard3/SkillDamage3Physical, $SkillCard3/SkillDamage3Magic
	),
]
@onready var _tooltip: RocoEdgeTooltipBubble = $SkillTooltip


func _ready() -> void:
	for card in _cards:
		card.background.mouse_entered.connect(_show_tooltip.bind(card))
		card.background.mouse_exited.connect(_tooltip.request_hide)
		card.background.gui_input.connect(_scroll_tooltip.bind(card))


func set_catalog(catalog: RocoEdgeOfficialCatalog) -> void:
	_catalog = catalog


func show_pet(pet: RocoEdgeSpirit) -> void:
	var skills: Array[RocoEdgeSpiritSkill] = []
	if pet != null:
		skills = pet.skills()
	for index in range(_cards.size()):
		var card := _cards[index]
		var skill: RocoEdgeSpiritSkill = skills[index] if index < skills.size() else null
		var definition: RocoEdgeCatalogSkill = _catalog.skill(skill.id()) if skill != null else RocoEdgeCatalogSkill.empty()
		card.name.text = (definition.name if definition.found else _catalog.skill_name(skill.id())) if skill != null else ""
		card.power.text = definition.power_label() if skill != null else ""
		card.speed.text = integer_stat(definition.has_speed, definition.speed) if skill != null else ""
		var maximum := definition.pp_max
		var remaining := skill.pp() if skill != null else 0
		card.pp.text = "%d/%d" % [remaining, maximum] if maximum > 0 else "PP %d" % remaining if skill != null else ""
		card.pp_bar.value = clampf(float(remaining) / float(maximum), 0, 1) if maximum > 0 else 0
		var damage_type := definition.damage_type
		var attack: String = ATTACK_NAMES.get(damage_type, "未知")
		card.tooltip = (
			"[color=#ff752e]%s[/color]\n攻击类型：%s\n出招速度：%s\n威力：%s\n%s" % [
				RocoEdgeTooltipBubble.escape(card.name.text), attack, integer_stat(definition.has_speed, definition.speed), definition.power_label(), RocoEdgeTooltipBubble.escape(RocoEdgeTooltipBubble.skill_record_description(definition))
			]
			if skill != null else ""
		)
		var element_id := definition.element_id
		card.element.texture = RocoEdgeOfficialCatalog.element_icon(element_id)
		card.element.visible = card.element.texture != null
		card.physical_damage.visible = damage_type == 1
		card.magic_damage.visible = damage_type == 2
	_tooltip.visible = false


func _show_tooltip(card: Card) -> void:
	if card.tooltip.is_empty():
		return
	_tooltip.show_tip(card.background, card.tooltip, 248.0, 780.0, 142.0)


func _scroll_tooltip(event: InputEvent, card: Card) -> void:
	if event is InputEventMouseMotion and (event as InputEventMouseMotion).button_mask == 0:
		if not _tooltip.is_for(card.background):
			_show_tooltip(card)
		return
	if _tooltip.is_for(card.background) and _tooltip.scroll_from(event):
		card.background.accept_event()
